import XCTest

extension XCUIApplication {
    @MainActor func keepWithoutPiste(file: StaticString = #filePath, line: UInt = #line) {
        let button = buttons["noPisteChoice"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), file: file, line: line)
        button.tap()
        XCTAssertTrue(button.waitForNonExistence(timeout: 8), file: file, line: line)
    }
}

@MainActor final class PisteChoiceUITests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: 12))
        element.tap()
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func stop() {
        XCTAssertTrue(app.staticTexts["liveRideTime"].wait(for: \.label, toEqual: "00:00:40", timeout: 15))
        tap(app.buttons["stop"])
        XCTAssertTrue(app.buttons["noPisteChoice"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "noPisteChoice").count, 1)
    }

    func testFailedStopThenRetryAndRepeatChoice() {
        continueAfterFailure = false
        app.launchArguments = ["-skiFixture", "pisteWriteFailures"]
        app.launch()
        tap(app.buttons["start"])
        XCTAssertTrue(app.staticTexts["liveRideTime"].wait(for: \.label, toEqual: "00:00:40", timeout: 15))
        tap(app.buttons["stop"])
        let retry = app.buttons["retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["noPisteChoice"].exists)
        retry.tap()
        tap(app.buttons["noPisteChoice"])
        let alert = app.alerts["Auswahl konnte nicht gespeichert werden"]
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        capture("Gespeicherte Abfahrt nach Zuordnungsfehler")
        alert.buttons["OK"].tap()
        app.keepWithoutPiste()
        XCTAssertTrue(app.staticTexts["summaryRideTime"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["summaryRideTime"].label, "00:00:40")
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertEqual(app.buttons.matching(identifier: "session").count, 1)
    }

    func testTwoStopsReopenCreateAndChooseExisting() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestMovingReplay", "-appearance", "light"]
        app.launch()
        tap(app.buttons["start"])
        stop()
        capture("Gespeicherte Abfahrt ohne Treffer")
        tap(app.buttons["recordBeforeChoice"])
        stop()
        app.terminate()
        app.launchArguments = store + ["-appearance", "dark"]
        app.launch()
        tap(app.buttons["newPisteChoice"])
        tap(app.buttons["Abbrechen"])
        tap(app.buttons["newPisteChoice"])
        let field = app.textFields["pisteName"]
        tap(field)
        field.typeText("Sonnenhang")
        tap(app.buttons["savePiste"])
        let piste = app.buttons["Sonnenhang"]
        XCTAssertTrue(piste.waitForExistence(timeout: 8))
        capture("Zweite Abfahrt mit gespeicherter Piste")
        tap(piste)
        XCTAssertTrue(app.buttons["noPisteChoice"].waitForNonExistence(timeout: 8))
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertTrue(app.staticTexts["Sonnenhang"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "session").count, 2)
        XCTAssertFalse(app.staticTexts["Ohne Piste"].exists)
        tap(app.buttons["historyOrder"])
        tap(app.buttons["Chronologisch"])
        XCTAssertFalse(app.staticTexts["Sonnenhang"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "session").count, 2)
        app.terminate()
        app.launchArguments = store + ["-skiTestMovingReplay"]
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(piste)
        XCTAssertTrue(app.buttons["pisteRide"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "pisteRide").count, 2)
        XCTAssertFalse(app.buttons["newPisteChoice"].exists)

        tap(app.tabBars.buttons["Aufnahme"])
        tap(app.buttons["pisteMenu"])
        tap(piste)
        tap(app.buttons["start"])
        XCTAssertTrue(app.staticTexts["liveRideTime"].wait(for: \.label, toEqual: "00:00:40", timeout: 15))
        XCTAssertEqual(app.staticTexts["activePiste"].label, "Sonnenhang")
        tap(app.buttons["stop"])
        XCTAssertTrue(app.buttons["pisteMenu"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["start"].isHittable)
        XCTAssertFalse(app.buttons["noPisteChoice"].exists)
        XCTAssertFalse(app.buttons["recognizedPiste"].exists)
    }
}
