import XCTest

@MainActor final class BaseUITests: XCTestCase {
    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        element.tap()
    }

    func testRecordRestartDetailsAndDelete() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-skiTestStore", UUID().uuidString]
        app.launch()
        tap(app.buttons["start"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 8))
        let elapsed = app.staticTexts["elapsed"]
        // Accessibility polling can miss an exact second on a busy simulator.
        // Confirm that the recording clock actually advances by at least two seconds.
        let advanced = NSPredicate { object, _ in
            guard let element = object as? XCUIElement, element.exists else { return false }
            let parts = element.label.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 3 else { return false }
            let seconds = parts[0] * 3600 + parts[1] * 60 + parts[2]
            return seconds >= 2 && seconds < 30
        }
        let expectation = XCTNSPredicateExpectation(predicate: advanced, object: elapsed)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed)
        app.terminate()
        app.launch()
        tap(app.buttons["resume"])
        tap(app.buttons["stop"])
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertTrue(app.navigationBars["Meine Fahrten"].waitForExistence(timeout: 5))
        tap(app.buttons["session"].firstMatch)
        XCTAssertTrue(app.navigationBars["Details"].waitForExistence(timeout: 5))
        tap(app.buttons["delete"])
        tap(app.alerts.buttons["Löschen"])
        XCTAssertTrue(app.staticTexts["Noch keine Sitzungen"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertTrue(app.staticTexts["Noch keine Sitzungen"].waitForExistence(timeout: 5))
    }

    func testFinishAndDeleteAll() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-skiFixture", "interrupted"]
        app.launch()
        tap(app.buttons["finish"])
        tap(app.tabBars.buttons["Einstellungen"])
        tap(app.buttons["deleteAll"])
        tap(app.alerts.buttons["Alle löschen"])
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertTrue(app.staticTexts["Noch keine Sitzungen"].waitForExistence(timeout: 5))
    }
}
