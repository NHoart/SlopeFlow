import XCTest

@MainActor final class ShortcutGuideTests: XCTestCase {
    func testGuideHasBothPhrasesAndSingleActionAssignment() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-skiFixture", "empty"]
        app.launch()
        app.tabBars.buttons["Einstellungen"].tap()
        app.buttons["recordingShortcuts"].tap()
        for text in ["Aufnahme mit SlopeFlow starten", "Aufnahme mit SlopeFlow stoppen",
                     "SlopeFlow Aufnahme umschalten", "Auf Rückseite tippen → Dreimal tippen"] {
            let item = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), text)
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
    }
}
