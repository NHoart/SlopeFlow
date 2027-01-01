import XCTest

@MainActor final class PisteHistoryUITests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        element.tap()
    }

    private func create(_ name: String) {
        tap(app.buttons["createPiste"])
        let field = app.textFields["pisteName"]
        tap(field)
        field.typeText(name)
        tap(app.buttons["savePiste"])
        XCTAssertTrue(field.waitForNonExistence(timeout: 8))
    }

    func testHistoryAfterStopAndRestart() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestReplay"]
        app.launch()
        tap(app.buttons["start"])
        tap(app.buttons["liveRoute"])
        let complete = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'route' AND value CONTAINS '121 Punkte'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 30))
        tap(app.buttons["liveStop"])
        app.keepWithoutPiste()
        let time = app.staticTexts["summaryRideTime"]
        XCTAssertTrue(time.waitForExistence(timeout: 8))
        let savedTime = time.label
        XCTAssertNotEqual(savedTime, "–")
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertTrue(app.staticTexts["Ohne Piste"].waitForExistence(timeout: 8))
        tap(app.buttons["session"].firstMatch)
        create("Nord")
        tap(app.buttons["openPisteHistory"])
        XCTAssertTrue(app.staticTexts["singlePisteRide"].waitForExistence(timeout: 8))
        tap(app.navigationBars.buttons.firstMatch)
        create("West")
        tap(app.navigationBars.buttons.firstMatch)
        XCTAssertTrue(app.staticTexts["West"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Nord"].exists)
        XCTAssertFalse(app.staticTexts["Ohne Piste"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "session").count, 1)
        app.terminate()

        app.launchArguments = store
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["Nord"])
        XCTAssertTrue(app.staticTexts["noPisteRides"].waitForExistence(timeout: 8))
        tap(app.navigationBars.buttons.firstMatch)
        tap(app.buttons["West"])
        let ride = app.buttons["pisteRide"].firstMatch
        XCTAssertTrue(ride.waitForExistence(timeout: 8))
        XCTAssertTrue(ride.label.contains("Fahrzeit \(savedTime)"), ride.label)
        tap(ride)
        XCTAssertTrue(app.descendants(matching: .any)["route"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["speedReading"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.descendants(matching: .any)["speedReading"].firstMatch.label, "Punkt 1 von 121 · 28,8 km/h")
        tap(app.tabBars.buttons["Aufnahme"])
        for _ in 0..<2 {
            tap(app.buttons["pisteMenu"])
            tap(app.buttons["West"])
            tap(app.buttons["start"])
            XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["openPisteHistory"].exists)
            tap(app.buttons["stop"])
        }
        tap(app.buttons["openPisteHistory"])
        XCTAssertEqual(app.buttons.matching(identifier: "pisteRide").count, 3)
        tap(app.buttons["compareRides"])
        XCTAssertTrue(app.staticTexts["notesA"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["notesA"].label, "Keine GPS-Punkte.")
        tap(app.buttons["chooseB"])
        let replay = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Jan'")).firstMatch
        tap(replay)
        let speed = app.descendants(matching: .any).matching(
            NSPredicate(format: "value CONTAINS 'Fahrt B, 28,8'")).firstMatch
        XCTAssertTrue(speed.waitForExistence(timeout: 8))
        let timeRow = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == 'Fahrzeit' AND value CONTAINS %@", "Fahrt B, \(savedTime)")).firstMatch
        XCTAssertTrue(timeRow.waitForExistence(timeout: 8))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        app.swipeUp()
        XCTAssertTrue(app.descendants(matching: .any)["route"].firstMatch.waitForExistence(timeout: 8))
        let legend = app.descendants(matching: .any)["speedLegend"].firstMatch
        for _ in 0..<3 {
            if legend.exists && legend.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(legend.isHittable)
        XCTAssertEqual(app.descendants(matching: .any)["speedReading"].firstMatch.label, "Punkt 1 von 121 · 28,8 km/h")
        let trace = XCTAttachment(screenshot: app.screenshot())
        trace.name = "Vergleich mit GPS-Spur B"
        trace.lifetime = .keepAlways
        add(trace)
        app.terminate()
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["West"])
        tap(app.buttons["compareRides"])
        XCTAssertTrue(app.buttons["chooseA"].waitForExistence(timeout: 8))
        tap(app.tabBars.buttons["Aufnahme"])
        tap(app.buttons["start"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 15))
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertFalse(app.buttons["chooseA"].exists)
        tap(app.tabBars.buttons["Aufnahme"])
        tap(app.buttons["stop"])
    }
}
