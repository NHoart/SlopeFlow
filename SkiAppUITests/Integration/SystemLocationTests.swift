// Opt in only on an empty test simulator. Reset location privacy before each
// case. Drive the second case with the start/clear commands from PLAN.md.
#if targetEnvironment(simulator) && SKI_SYSTEM_CHECK
    import XCTest

    @MainActor final class SystemLocationTests: XCTestCase {
        private let app = XCUIApplication()
        private let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        private var signal: XCUIElement { app.descendants(matching: .any)["signal"].firstMatch }

        private func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        private func request(_ choices: [String]) {
            continueAfterFailure = false
            app.launch()
            XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
            let alert = system.alerts.firstMatch
            XCTAssertFalse(alert.waitForExistence(timeout: 2))
            XCTAssertEqual(signal.label, "GPS inaktiv")
            capture("Beim Öffnen")
            app.buttons["start"].tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 8))
            capture("Standortfreigabe")
            let buttons = alert.buttons.matching(NSPredicate(format: "label IN %@", choices))
            XCTAssertEqual(buttons.count, 1, alert.debugDescription)
            buttons.firstMatch.tap()
        }

        func testDeny() {
            request(["Nicht erlauben", "Don’t Allow", "Don't Allow"])
            XCTAssertTrue(signal.wait(for: \.label, toEqual: "Standortzugriff abgelehnt", timeout: 8))
            XCTAssertTrue(app.buttons["start"].exists)
            XCTAssertFalse(app.buttons["stop"].exists)
            capture("Abgelehnt")
        }

        private func allowAndCountDown() {
            request([
                "Beim Verwenden der App erlauben", "Beim Verwenden der App", "Allow While Using App",
                "Allow While Using the App",
            ])
            XCTAssertTrue(app.staticTexts["countdown"].waitForExistence(timeout: 4))
            XCTAssertFalse(app.buttons["stop"].exists)
            capture("GPS-Vorbereitung")
        }

        func testAllowAndStartWhileBackgrounded() {
            allowAndCountDown()
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
            XCTContext.runActivity(named: "Countdown in background") { _ in _ = sleep(10) }
            app.activate()
            XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 8))
            let elapsed = app.staticTexts["elapsed"].label.split(separator: ":").compactMap { Int($0) }
            XCTAssertEqual(elapsed.count, 3)
            XCTAssertGreaterThanOrEqual(elapsed.last ?? 0, 4)
            capture("Aufnahme nach App-Wechsel")
            app.buttons["stop"].tap()
            XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
            app.tabBars.buttons["Meine Fahrten"].tap()
            app.buttons["session"].firstMatch.tap()
            let delete = app.buttons["delete"]
            for _ in 0..<4 where !delete.isHittable { app.swipeUp() }
            delete.tap()
            app.alerts.buttons["Löschen"].tap()
            XCTAssertTrue(app.staticTexts["Noch keine Sitzungen"].waitForExistence(timeout: 8))
        }

        func testAllowAndRecord() {
            allowAndCountDown()
            XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 15))
            XCTContext.runActivity(named: "Start simulated route") { _ in
                XCTAssertTrue(signal.wait(for: \.label, toEqual: "GPS-Signal vorhanden", timeout: 45))
            }
            let route = app.descendants(matching: .any)["route"].firstMatch
            app.buttons["liveRoute"].tap()
            XCTAssertTrue(route.waitForExistence(timeout: 6))
            capture("GPS live")
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
            XCTContext.runActivity(named: "Background checkpoints") { _ in _ = sleep(12) }
            app.activate()
            XCTAssertTrue(route.waitForExistence(timeout: 8))
            capture("Wieder aktiv")
            XCTContext.runActivity(named: "Clear simulated route") { _ in
                XCTAssertTrue(
                    app.staticTexts["liveSignal"].wait(
                        for: \.label, toEqual: "GPS-Signal verloren · Suche läuft", timeout: 35))
            }
            capture("Signalverlust")
            let count = route.value as? String
            XCTAssertNotNil(count)
            app.buttons["liveStop"].tap()
            XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
            XCTAssertEqual(signal.label, "GPS inaktiv")
            XCTContext.runActivity(named: "Simulate after stop") { _ in _ = sleep(12) }
            app.terminate()
            app.launch()
            XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
            app.tabBars.buttons["Meine Fahrten"].tap()
            XCTAssertEqual(app.buttons.matching(identifier: "session").count, 1)
            app.buttons["session"].firstMatch.tap()
            XCTAssertTrue(route.waitForExistence(timeout: 8))
            XCTAssertEqual(route.value as? String, count)
            capture("Nach Neustart")
            let delete = app.buttons["delete"]
            for _ in 0..<4 where !delete.isHittable { app.swipeUp() }
            delete.tap()
            app.alerts.buttons["Löschen"].tap()
            XCTAssertTrue(app.staticTexts["Noch keine Sitzungen"].waitForExistence(timeout: 8))
            app.terminate()
            app.launch()
            app.tabBars.buttons["Meine Fahrten"].tap()
            XCTAssertTrue(app.staticTexts["Noch keine Sitzungen"].waitForExistence(timeout: 8))
        }
    }
#endif
