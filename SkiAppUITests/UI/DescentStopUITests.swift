import XCTest

@MainActor final class DescentStopUITests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        element.tap()
    }

    private func checkDetails(_ name: String) {
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        let first = app.buttons["descentStop1"]
        let second = app.buttons["descentStop2"]
        XCTAssertTrue(app.navigationBars["Details"].waitForExistence(timeout: 8))
        let route = app.descendants(matching: .any)["route"].firstMatch
        for _ in 0..<8 {
            if second.exists && second.isHittable && second.frame.maxY < app.tabBars.firstMatch.frame.minY { break }
            // Keep the map and both duration labels in the same screenshot.
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.58))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(route.isHittable)
        XCTAssertTrue(second.isHittable)
        XCTAssertEqual(first.label, "Stopp 1, 3 Sekunden, Messpunkt 22")
        XCTAssertEqual(second.label, "Stopp 2, 15 Sekunden, Messpunkt 50")
        XCTAssertFalse(app.buttons["descentStop3"].exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
        tap(second)
        let reading = app.descendants(matching: .any)["speedReading"].firstMatch
        for _ in 0..<3 {
            if reading.exists && reading.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertEqual(reading.label, "Punkt 50 von 109 · 0,0 km/h")
        XCTAssertTrue(app.sliders["speedPoint"].exists)
    }

    func testStopsAfterRecordingAndReopeningInDarkMode() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestStopReplay", "-appearance", "light"]
        app.launch()
        tap(app.buttons["start"])
        tap(app.buttons["liveRoute"])
        // Wait for the final fix even when the simulator is still warming up.
        let complete = NSPredicate(format: "identifier == 'route' AND value CONTAINS '109 Punkte'")
        XCTAssertTrue(app.descendants(matching: .any).matching(complete).firstMatch.waitForExistence(timeout: 30))
        tap(app.buttons["liveStop"])
        app.keepWithoutPiste()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
        checkDetails("Stopps hell")
        app.terminate()
        app.launchArguments = store + ["-appearance", "dark", "-UIPreferredContentSizeCategoryName",
                                       "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        checkDetails("Stopps dunkel, große Schrift")
    }
}
