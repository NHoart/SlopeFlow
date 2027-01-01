// Opt in on a dedicated, German iOS 27.3 simulator.
// Creates shortcuts in Apple's editor and recordings in the simulator app.
#if targetEnvironment(simulator) && SKI_SHORTCUT_CHECK
    import XCTest

    @MainActor final class ShortcutSystemTests: XCTestCase {
        private let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        private let app = XCUIApplication(bundleIdentifier: "local.noah.SkiApp")

        private func createAndRun(_ title: String) {
            shortcuts.launch()
            if shortcuts.buttons["Fortfahren"].waitForExistence(timeout: 2) {
                shortcuts.buttons["Fortfahren"].tap()
            }
            if shortcuts.buttons["Alle Kurzbefehle"].exists { shortcuts.buttons["Alle Kurzbefehle"].tap() }
            shortcuts.buttons["main.button.newshortcut"].tap()
            if shortcuts.buttons["Editor"].waitForExistence(timeout: 3) { shortcuts.buttons["Editor"].tap() }
            let field = shortcuts.searchFields.firstMatch
            field.tap()
            field.typeText("SlopeFlow")
            XCTAssertTrue(shortcuts.cells[title].waitForExistence(timeout: 10))
            let shot = XCTAttachment(screenshot: shortcuts.screenshot())
            shot.name = title
            shot.lifetime = .keepAlways
            add(shot)
            shortcuts.cells[title].tap()
            runShortcut()
        }

        private func runShortcut() {
            shortcuts.buttons["wiedergeben"].tap()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        }

        private func coldLaunch(_ title: String, allow: Bool = true) {
            continueAfterFailure = false
            app.terminate()
            app.resetAuthorizationStatus(for: .location)
            createAndRun(title)
            let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
            XCTAssertTrue(prompt.waitForExistence(timeout: 15))
            let choices = allow ? ["Beim Verwenden der App erlauben", "Beim Verwenden der App"] : ["Nicht erlauben"]
            prompt.buttons.matching(NSPredicate(format: "label IN %@", choices)).firstMatch.tap()
        }

        private func checkStarted() {
            XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 25))
            XCTAssertEqual(app.staticTexts["status"].label, "Aufnahme läuft")
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Aufnahme läuft"
            shot.lifetime = .keepAlways
            add(shot)
        }

        private func checkSaved() {
            XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["summaryRecordingTime"].exists)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Letzte Fahrt"
            shot.lifetime = .keepAlways
            add(shot)
        }

        func testColdToggleAndSave() {
            coldLaunch("SlopeFlow Aufnahme umschalten")
            checkStarted()
            shortcuts.activate()
            runShortcut()
            checkSaved()
        }

        func testDeniedToggleStaysIdle() {
            coldLaunch("SlopeFlow Aufnahme umschalten", allow: false)
            let signal = app.descendants(matching: .any)["signal"].firstMatch
            XCTAssertTrue(signal.wait(for: \.label, toEqual: "Standortzugriff abgelehnt", timeout: 10))
            XCTAssertTrue(app.buttons["start"].exists)
            XCTAssertFalse(app.buttons["stop"].exists)
            XCTAssertFalse(app.staticTexts["countdown"].exists)
        }

        func testColdStartAndSeparateStop() {
            coldLaunch("Aufnahme starten")
            checkStarted()
            createAndRun("Aufnahme stoppen")
            checkSaved()
        }
    }
#endif
