import XCTest

@MainActor final class TurnSummaryTests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        element.tap()
    }

    private func checkTotal(_ value: String) {
        let total = app.staticTexts["turnTotal"]
        XCTAssertTrue(total.waitForExistence(timeout: 8))
        XCTAssertEqual(total.label, "Kurven (geschätzt) · \(value)")
    }

    private func openDetails() {
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        let total = app.staticTexts["turnTotal"]
        for _ in 0..<7 {
            if total.exists && total.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(total.isHittable)
    }

    func testStraightReplayStopDetailAndCorrection() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestReplay"]
        app.launch()
        tap(app.buttons["start"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["turnTotal"].exists)
        tap(app.buttons["stop"])
        app.keepWithoutPiste()
        checkTotal("0")
        XCTAssertTrue(app.buttons["start"].isHittable)
        openDetails()
        checkTotal("0")
        XCTAssertEqual(app.staticTexts["turnRun1"].label, "Abfahrt 1 · 0")
        let segment = app.buttons["segment"].firstMatch
        // The translucent tab bar can cover the centre of a partially
        // hittable row. Bring the entire menu button into view.
        for _ in 0..<3 {
            if segment.exists && segment.isHittable && segment.frame.maxY < app.tabBars.firstMatch.frame.minY { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(segment.label.contains("Abfahrt"))
        tap(segment)
        tap(app.buttons["Pause"].firstMatch)
        XCTAssertTrue(app.buttons["manualOverride"].firstMatch.waitForExistence(timeout: 8))
        app.terminate()
        app.launchArguments = store
        app.launch()
        checkTotal("–")
    }

    func testMotionConfirmedArcsAfterStopAndRelaunch() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestMotionReplay"]
        app.launch()
        tap(app.buttons["start"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["turnTotal"].exists)
        tap(app.buttons["stop"])
        app.keepWithoutPiste()
        checkTotal("6")
        XCTAssertTrue(app.staticTexts["turnExplanation"].label.contains("Bewegungssensoren"))
        app.terminate()
        app.launchArguments = store
        app.launch()
        checkTotal("6")
        openDetails()
        checkTotal("6")
        XCTAssertEqual(app.staticTexts["turnRun1"].label, "Abfahrt 1 · 6")
        XCTAssertTrue(app.staticTexts["turnExplanation"].label.contains("Bewegungssensoren"))
    }

    func testPartialGPSCountAfterStopAndRelaunch() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestPartialTurns"]
        app.launch()
        tap(app.buttons["start"])
        tap(app.buttons["liveRoute"])
        let complete = NSPredicate(format: "identifier == 'route' AND value CONTAINS '61 Punkte'")
        XCTAssertTrue(app.descendants(matching: .any).matching(complete).firstMatch.waitForExistence(timeout: 15))
        tap(app.buttons["liveStop"])
        app.keepWithoutPiste()
        checkTotal("Teilwert 5")
        XCTAssertTrue(app.staticTexts["turnExplanation"].label.contains("Gesamtsumme bleibt offen"))
        app.terminate()
        app.launchArguments = store
        app.launch()
        checkTotal("Teilwert 5")
        openDetails()
        checkTotal("Teilwert 5")
        XCTAssertEqual(app.staticTexts["turnRun1"].label, "Abfahrt 1 · Teilwert 5")
        XCTAssertFalse(app.staticTexts["turnExplanation"].label.contains("Bewegungssensoren"))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDropoutShowsSeparateSectionsWithoutTotal() {
        continueAfterFailure = false
        app.launchArguments = ["-skiFixture", "dropout", "-appearance", "dark"]
        app.launch()
        tap(app.buttons["start"])
        tap(app.buttons["stop"])
        app.keepWithoutPiste()
        checkTotal("–")
        checkSections()
        openDetails()
        checkTotal("–")
        checkSections()
    }

    private func checkSections() {
        XCTAssertEqual(app.staticTexts["turnRun1"].label, "Abschnitt 1 · 0")
        XCTAssertEqual(app.staticTexts["turnRun2"].label, "Abschnitt 2 · 0")
        XCTAssertTrue(app.staticTexts["turnExplanation"].label.contains("GPS-Lücke"))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.lifetime = .keepAlways
        add(capture)
    }
}
