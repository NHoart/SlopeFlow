import XCTest

@MainActor final class CorrectionTests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        element.tap()
    }

    private func openSection(manual: Bool) -> XCUIElement {
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        let section = app.buttons[manual ? "manualOverride" : "segment"].firstMatch
        for _ in 0..<6 {
            if section.exists && section.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(section.isHittable)
        return section
    }

    func testCorrectAndUndoAcrossRelaunches() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestReplay"]
        app.launch()
        tap(app.buttons["start"])
        tap(app.buttons["liveRoute"])
        // The live map appears while the replay is still delivering fixes.
        let complete = NSPredicate(format: "identifier == 'route' AND value == '1 Teilstücke, 121 Punkte'")
        XCTAssertTrue(app.descendants(matching: .any).matching(complete).firstMatch.waitForExistence(timeout: 30))
        tap(app.buttons["liveStop"])
        app.keepWithoutPiste()
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
        let original = openSection(manual: false)
        let label = original.label
        XCTAssertTrue(label.contains("Abfahrt"))
        tap(original)
        tap(app.buttons["Pause"].firstMatch)
        XCTAssertTrue(app.buttons["manualOverride"].firstMatch.waitForExistence(timeout: 6))

        app.terminate()
        app.launchArguments = store
        app.launch()
        let edited = openSection(manual: true)
        XCTAssertTrue(edited.label.contains("Pause"))
        tap(edited)
        tap(app.buttons["Zurücksetzen"].firstMatch)
        XCTAssertTrue(edited.waitForNonExistence(timeout: 6))

        app.terminate()
        app.launch()
        XCTAssertEqual(openSection(manual: false).label, label)
        XCTAssertFalse(app.buttons["manualOverride"].firstMatch.exists)
        app.swipeUp()
        tap(app.buttons["delete"])
        tap(app.alerts.buttons["Löschen"])
    }
}
