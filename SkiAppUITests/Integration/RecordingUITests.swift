import XCTest

@MainActor final class RecordingUITests: XCTestCase {
    private let app = XCUIApplication()

    func testCountdownCancelAndDoubleTapThroughDashboard() {
        continueAfterFailure = false
        app.launchArguments = ["-skiTestStore", UUID().uuidString, "-skiTestReplay", "-appearance", "dark"]
        app.launch()
        let start = app.buttons["start"]
        let stop = app.buttons["stop"]
        let count = app.staticTexts["countdown"]
        let cancel = app.buttons["cancelStart"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(count.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["countdownHint"].isHittable)
        XCTAssertFalse(stop.exists)
        XCTAssertTrue(cancel.isHittable)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Countdown"
        shot.lifetime = .keepAlways
        add(shot)
        cancel.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 4))
        XCTAssertFalse(stop.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        let before = ContinuousClock.now
        start.doubleTap()
        XCTAssertTrue(count.waitForExistence(timeout: 3))
        XCTAssertTrue(stop.waitForExistence(timeout: 15))
        XCTAssertGreaterThanOrEqual(before.duration(to: .now), .seconds(5))
        XCTAssertFalse(cancel.exists)
        stop.tap()
        app.keepWithoutPiste()
        XCTAssertTrue(app.staticTexts["summaryMaximum"].waitForExistence(timeout: 8))
        app.tabBars.buttons["Meine Fahrten"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "session").count, 1)
    }

    func testBackgroundWithoutLiveGPSCancelsCountdown() {
        launch("dropout")
        XCTAssertTrue(app.buttons["cancelStart"].waitForExistence(timeout: 3))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Start abgebrochen'"))
            .firstMatch.isHittable)
        XCTAssertFalse(app.buttons["stop"].exists)
    }

    private func launch(_ fixture: String) {
        continueAfterFailure = false
        app.launchArguments = ["-skiFixture", fixture]
        app.launch()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
        app.buttons["start"].tap()
    }

    func testMovingTimeFromManualStartToHistoryAndRelaunch() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestMovingReplay"]
        app.launch()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 10))
        app.buttons["start"].tap()
        let estimate = app.staticTexts["liveRideTime"]
        XCTAssertTrue(estimate.wait(for: \.label, toEqual: "00:00:40", timeout: 12))
        app.buttons["stop"].tap()
        app.keepWithoutPiste()
        let result = app.staticTexts["summaryRideTime"]
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertEqual(result.label, "00:00:40")
        XCTAssertEqual(app.staticTexts["summaryRecordingTime"].label, "Aufnahmedauer 00:00:55")
        XCTAssertTrue(app.buttons["start"].isHittable)
        app.terminate()
        app.launchArguments = store
        app.launch()
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertEqual(result.label, "00:00:40")
        app.tabBars.buttons["Meine Fahrten"].tap()
        let row = app.buttons["session"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("Fahrzeit 00:00:40"), row.label)
        row.tap()
        let time = app.descendants(matching: .any)["detailRideTime"].firstMatch
        XCTAssertTrue(time.waitForExistence(timeout: 8))
        XCTAssertTrue(time.label.contains("00:00:40") || time.value as? String == "00:00:40", time.debugDescription)
    }

    func testStopWithoutMeasurementsAndRecordAgain() {
        launch("empty")
        for attempt in 1...2 {
            XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 6))
            XCTAssertFalse(app.staticTexts["summaryMaximum"].exists)
            app.buttons["stop"].tap()
            XCTAssertTrue(app.staticTexts["summaryExplanation"].waitForExistence(timeout: 6))
            XCTAssertEqual(app.staticTexts["summaryRideTime"].label, "–")
            XCTAssertEqual(app.staticTexts["summaryMaximum"].label, "–")
            XCTAssertEqual(app.staticTexts["summaryAverage"].label, "–")
            XCTAssertTrue(app.buttons["start"].isHittable)
            if attempt == 1 { app.buttons["start"].tap() }
        }
    }

    func testSavedSpeedsOnDashboardAndAfterRelaunch() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestReplay", "-appearance", "light"]
        app.launch()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
        app.buttons["start"].tap()
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 15))
        app.buttons["stop"].tap()
        app.keepWithoutPiste()
        checkSpeeds()
        app.terminate()
        app.launchArguments = store + ["-appearance", "dark"]
        app.launch()
        checkSpeeds()
    }

    private func checkSpeeds() {
        let maximum = app.staticTexts["summaryMaximum"]
        XCTAssertTrue(maximum.waitForExistence(timeout: 6))
        XCTAssertTrue(maximum.isHittable)
        XCTAssertEqual(maximum.label, "28,8 km/h")
        XCTAssertEqual(app.staticTexts["summaryAverage"].label, "28,8 km/h")
        XCTAssertFalse(app.staticTexts["summaryExplanation"].exists)
        XCTAssertTrue(app.buttons["start"].isHittable)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testDeniedShowsReasonAndDoesNotSave() {
        launch("denied")
        XCTAssertTrue(
            app.staticTexts["Standortzugriff fehlt. Prüfe die Ortungsdienste in den iPhone-Einstellungen."]
                .waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["stop"].exists)
        app.tabBars.buttons["Meine Fahrten"].tap()
        XCTAssertFalse(app.buttons["session"].exists)
    }

    func testReplayLiveRouteAndSavedDetailRespectDropout() {
        launch("dropout")
        let live = app.buttons["liveRoute"]
        XCTAssertTrue(live.waitForExistence(timeout: 15))
        live.tap()
        let route = app.descendants(matching: .any)["route"].firstMatch
        let complete = NSPredicate(format: "identifier == 'route' AND value CONTAINS '101 Punkte'")
        XCTAssertTrue(app.descendants(matching: .any).matching(complete).firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(route.value as? String, "2 Teilstücke, 101 Punkte")
        XCTAssertEqual(app.staticTexts["liveSignal"].label, "GPS-Signal vorhanden")
        let legend = app.descendants(matching: .any)["speedLegend"].firstMatch
        XCTAssertFalse(legend.exists)
        XCTAssertFalse(app.sliders["speedPoint"].exists)
        app.buttons["liveStop"].tap()
        app.keepWithoutPiste()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 6))
        XCTAssertFalse(live.exists)
        XCTAssertTrue(app.staticTexts["summaryMaximum"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["summaryMaximum"].label, "28,8 km/h")
        app.tabBars.buttons["Meine Fahrten"].tap()
        app.buttons["session"].firstMatch.tap()
        XCTAssertTrue(route.waitForExistence(timeout: 6))
        XCTAssertEqual(route.value as? String, "2 Teilstücke, 101 Punkte")
        XCTAssertTrue(legend.waitForExistence(timeout: 6))
        app.swipeUp(velocity: .slow)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Gespeicherte Spur mit GPS-Lücke"
        image.lifetime = .keepAlways
        add(image)
    }
}
